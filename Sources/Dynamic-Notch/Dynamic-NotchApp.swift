import AppKit
import SwiftUI
import Combine
import OSLog
import QuartzCore
import ServiceManagement

final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class DynamicNotchPanel: NSPanel {
    var dismissOnEscape: (() -> Bool)?
    var compactScroll: ((NSEvent) -> Bool)?
    var compactClick: ((NSPoint) -> Bool)?
    private var handledCompactClick = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            handledCompactClick = compactClick?(convertPoint(toScreen: event.locationInWindow)) == true
            if handledCompactClick { return }
        case .leftMouseUp where handledCompactClick:
            handledCompactClick = false
            return
        case .scrollWheel:
            if compactScroll?(event) == true { return }
        default: break
        }
        super.sendEvent(event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53,
           (firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
           dismissOnEscape?() == true { return }
        super.keyDown(with: event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting(.capsLock)
        if event.keyCode == 53, modifiers.isEmpty,
           (firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
           dismissOnEscape?() == true { return true }
        let key = event.charactersIgnoringModifiers?.lowercased()
        // An accessory panel doesn't activate the app’s menu bar when it takes keyboard focus.
        let action: Selector?
        switch (modifiers, key) {
        case (.command, "a"): action = #selector(NSText.selectAll(_:))
        case (.command, "c"): action = #selector(NSText.copy(_:))
        case (.command, "v"): action = #selector(NSText.paste(_:))
        case (.command, "x"): action = #selector(NSText.cut(_:))
        default: action = nil
        }
        if let action, firstResponder is NSTextView, firstResponder?.tryToPerform(action, with: self) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class DynamicNotchAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let state: DynamicNotchState
    private let pointerLocation: () -> NSPoint
    private let defaults: UserDefaults
    private var panel: DynamicNotchPanel?
    private var screen: NSScreen?
    private var activeLayout: DisplayLayout?
    private var status: NSStatusItem?
    private var hoverTimer: Timer?
    private var displayLink: CADisplayLink?
    private var resize: NotchFrameMotion?
    private var motionInterval: OSSignpostIntervalState?
    private var lastDisplayTime: CFTimeInterval?
    private var lastPresentation: NotchPresentation = .idle
    private var menuTracking = false
    private var pointerHeldInside = false
    private var presentationObserver: AnyCancellable?
    private var preferencesObserver: AnyCancellable?
    private var appliedOptions: NotchConfiguration?
    private lazy var dashboardHotKey = DashboardHotKey { [weak self] in self?.openDashboard() }
    private lazy var dynamicWeatherOverlay = DynamicWeatherOverlayController(store: state.dynamicWeather) { [weak self] in
        self?.screen
    }
    private var localClick: Any?
    private var globalClick: Any?
    private var settingsWindow: NSWindow?
    private let settingsNavigation = SettingsNavigation()
    private var settingsShortcut: Any?
    private var started = false
    private var homeWindow: NSWindow?
    private var hover = NotchHover()
    private var artworkHover = ArtworkHover()
    private var mediaGesture = CompactMediaGesture()
    private var suppressHoverForSwipe = false
    private var openedFromMenu = false
    private var navigationGraceUntil: TimeInterval = 0

    override convenience init() {
        self.init(state: DynamicNotchState(), pointerLocation: { NSEvent.mouseLocation })
    }

    init(state: DynamicNotchState, pointerLocation: @escaping () -> NSPoint, defaults: UserDefaults = .standard) {
        self.state = state
        self.pointerLocation = pointerLocation
        self.defaults = defaults
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = DynamicNotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.delegate = self
        panel.title = "Dynamic Notch"
        panel.dismissOnEscape = { [weak self] in self?.handleEscape() == true }
        panel.compactClick = { [weak self] point in self?.activateCompact(at: point) == true }
        panel.compactScroll = { [weak self] event in self?.handleCompactScroll(event) ?? false }
        self.panel = panel
        installApplicationMenu()
        settingsShortcut = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
            guard let self, modifiers == .command, NSApp.modalWindow == nil,
                  NSApp.keyWindow?.attachedSheet == nil else { return event }
            switch event.charactersIgnoringModifiers {
            case ",":
                self.showSettings()
                return nil
            case "w" where event.window === self.settingsWindow:
                self.settingsWindow?.performClose(nil)
                return nil
            default: return event
            }
        }

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let symbol = NSImage(systemSymbolName: "capsule.portrait.bottomhalf.filled", accessibilityDescription: "Dynamic Notch")
        symbol?.isTemplate = true
        status.button?.image = symbol
        status.button?.toolTip = "Dynamic Notch"
        status.menu = NSMenu()
        status.menu?.delegate = self
        self.status = status

        NotificationCenter.default.addObserver(self, selector: #selector(updateDisplay),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(accessibilityChanged),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(clockChanged),
                                               name: .NSSystemClockDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuBeganTracking),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuEndedTracking),
                                               name: NSMenu.didEndTrackingNotification, object: nil)
        updateDisplay()
        state.startSystemMonitoring()
        dynamicWeatherOverlay.start()
        presentationObserver = Publishers.MergeMany([
            state.objectWillChange.eraseToAnyPublisher(), state.media.objectWillChange.eraseToAnyPublisher(),
            state.timerBoard.objectWillChange.eraseToAnyPublisher(), state.weather.objectWillChange.eraseToAnyPublisher(),
            state.agenda.objectWillChange.eraseToAnyPublisher(), state.advanced.objectWillChange.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.updatePresentation() }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            guard let self else { return }
            self.dismissOutside(at: self.pointerLocation())
        }
        localClick = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self else { return event }
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? self.pointerLocation()
            if let panel = self.panel, event.window === panel, let layout = self.activeLayout,
               self.containsPointer(point, in: panel.frame, layout: layout, hover: false) {
                self.pointerHeldInside = true
            } else {
                self.dismissOutside(at: point)
            }
            return event
        }
        preferencesObserver = state.advanced.$options.receive(on: RunLoop.main).sink { [weak self] options in
            self?.apply(options)
        }
        switch state.experience.startup {
        case .compact: break
        case .expanded: openDefaultPage()
        case .settings: showSettings()
        }
        started = true
    }

    private func apply(_ options: NotchConfiguration) {
        let previous = appliedOptions
        appliedOptions = options
        if previous?.shortcut != options.shortcut {
            state.advanced.shortcutError = dashboardHotKey.apply(options.shortcut) ? nil :
                "That shortcut is unavailable. Choose a different shortcut."
        }
        if previous?.polling != options.polling {
            state.media.setPollInterval(options.polling.mediaInterval)
            hoverTimer?.invalidate()
            let timer = Timer(timeInterval: options.polling.pointerInterval, target: self, selector: #selector(checkPointer),
                              userInfo: nil, repeats: true)
            timer.tolerance = options.polling.pointerInterval / 4
            RunLoop.main.add(timer, forMode: .common)
            hoverTimer = timer
        }
        status?.isVisible = options.menuBarIcon
        state.reconcileDestination()
        settingsWindow?.appearance = options.experience.appearance.appKit
        state.media.sessionPolicy = options.experience.sessionPolicy
        if previous?.experience.hiddenWidgets != options.experience.hiddenWidgets || previous?.enabled != options.enabled {
            state.workspace.setEnabled(options.enabled && state.widgetIsEnabled(.clipboard))
        }
        if previous?.experience != options.experience { state.objectWillChange.send() }
        if previous?.enabled != options.enabled || previous?.displays != options.displays ||
            previous?.defaultDisplay != options.defaultDisplay || previous?.radius != options.radius ||
            previous?.experience.compactWidth != options.experience.compactWidth ||
            previous?.experience.compactHeight != options.experience.compactHeight {
            if !options.enabled { setExpanded(false) }
            updateDisplay()
        }
    }

    private func displayLayout(_ screen: NSScreen) -> DisplayLayout {
        DisplayLayout(screen: screen, profile: state.advanced.profile(screen.dynamicNotchIdentifier),
                      radius: state.advanced.options.radius, experience: state.experience)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !started { return false }
        if settingsWindow?.isVisible == true || !state.advanced.options.menuBarIcon ||
            !state.advanced.options.enabled || screen.map({ !displayLayout($0).showsPanel }) == true { showSettings() }
        else { openDashboard() }
        return false
    }

    @objc private func updateDisplay() {
        let preferred = defaults.string(forKey: "Cove.display")
        guard let chosen = NSScreen.screens.first(where: { $0.dynamicNotchIdentifier == preferred })
                ?? NSScreen.screens.first(where: { DisplayLayout(screen: $0).notchWidth != nil })
                ?? NSScreen.main ?? NSScreen.screens.first, let panel else { return }
        let sameDisplay = screen?.dynamicNotchIdentifier == chosen.dynamicNotchIdentifier
        screen = chosen
        state.refreshCompactActivity()
        let layout = displayLayout(chosen)
        let geometryChanged = !sameDisplay || activeLayout?.hasSamePanelGeometry(as: layout) != true
        activeLayout = layout
        if !geometryChanged {
            if state.advanced.options.enabled && layout.showsPanel {
                if !panel.isVisible { panel.orderFrontRegardless() }
                updatePresentation()
            } else {
                setExpanded(false)
                stopResizing()
                panel.orderOut(nil)
            }
            return
        }
        stopResizing()
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary,
            layout.profile.fullscreen
                ? .fullScreenAuxiliary : .fullScreenNone]
        let root = DynamicNotchRoot(state: state, media: state.media, weather: state.weather, layout: layout,
                            open: { [weak self] in self?.openFromCap() },
                            close: { [weak self] in self?.setExpanded(false, suppressUntilExit: true) },
                            navigate: { [weak self] page in self?.navigate(to: page) },
                            escape: { [weak self] in self?.handleEscape() == true },
                            editDashboard: { [weak self] in self?.showHomeEditor() },
                            settings: { [weak self] in self?.showSettings() },
                            widgetSettings: { [weak self] widget in
                                switch widget {
                                case .media: self?.showSettingsPage(.media)
                                case .weather: self?.showSettingsPage(.weather)
                                case .dynamicWeather: self?.showSettingsPage(.dynamicWeather)
                                case .clipboard, .shelf: self?.showSettingsPage(.clipboard)
                                case .focus, .timer: self?.showSettingsPage(.timer)
                                default:
                                    self?.settingsNavigation.widget = widget
                                    self?.showSettingsPage(.widgets)
                                }
                            })
        installRoot(root.defaultAppStorage(defaults), in: panel)
        lastPresentation = state.presentation
        panel.setFrame(state.frame(in: layout), display: true)
        if state.advanced.options.enabled && layout.showsPanel { panel.orderFrontRegardless() }
        else {
            setExpanded(false)
            panel.orderOut(nil)
        }
        if started { dynamicWeatherOverlay.reconcile() }
    }

    private func installRoot<Content: View>(_ root: Content, in panel: DynamicNotchPanel) {
        if let host = panel.contentView as? NotchHostingView<Content> {
            host.rootView = root
        } else {
            let host = NotchHostingView(rootView: root)
            host.sizingOptions = []
            panel.contentView = host
        }
    }

    @objc private func woke() {
        state.catchUpTimers()
        state.awake.refreshExpiration()
        updateDisplay()
    }

    @objc private func clockChanged() { state.awake.refreshExpiration() }

    @objc private func accessibilityChanged() { updatePresentation() }

    private func openFromCap() { setExpanded(true) }

    private func navigate(to page: NotchPage) {
        state.showPage(page)
        keepOpenDuringNavigation()
    }

    private func keepOpenDuringNavigation() {
        // A control on the old surface can end up outside the smaller destination as it moves.
        navigationGraceUntil = ProcessInfo.processInfo.systemUptime + NotchMotion.navigationPointerGrace
        hover.reset(suppressUntilExit: false)
        updatePresentation()
    }

    private func activateCompact(at point: NSPoint) -> Bool {
        guard !state.expanded, let panel, let layout = activeLayout,
              state.advanced.options.enabled, state.advanced.options.openOnClick,
              layout.showsPanel, !menuTracking, NSApp.modalWindow == nil,
              !state.fileDragTargeted, !state.shelfDropTargeted,
              containsPointer(point, in: compactInputFrame(in: layout, actual: panel.frame),
                              layout: layout, hover: false) else { return false }
        NotchPerformance.signpost.emitEvent("Compact click accepted")
        state.showPage(.home)
        setExpanded(true)
        return true
    }

    private func setExpanded(_ open: Bool, suppressUntilExit: Bool = false) {
        guard let panel, state.expanded != open else { return }
        if open {
            guard state.advanced.options.enabled, activeLayout?.showsPanel == true else { return }
        }
        hover.reset(suppressUntilExit: suppressUntilExit)
        artworkHover = ArtworkHover()
        mediaGesture.reset()
        state.expanded = open
        state.hoverAcknowledged = false
        state.compactMediaPreview = false
        // Keep the compact panel eligible for a click even before the next pointer sample.
        panel.ignoresMouseEvents = false
        state.media.setNotchVisible(open)
        if !open {
            openedFromMenu = false
            navigationGraceUntil = 0
            pointerHeldInside = false
        }
        updatePresentation()
        if open {
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
    }

    private var wasPlaying = false

    private func updatePresentation() {
        let playing = state.playbackIsLive
        let shouldOpen = playing && !wasPlaying && defaults.bool(forKey: "Notch.mediaAutoOpen")
        wasPlaying = playing
        state.refreshCompactActivity()
        if shouldOpen, !state.expanded, state.advanced.options.enabled, state.tabIsEnabled(.media), !state.fileDragTargeted,
           settingsWindow?.isKeyWindow != true, !suppressHoverForSwipe,
           !mediaGesture.blocksHover(at: ProcessInfo.processInfo.systemUptime) {
            state.showPage(.home)
            openedFromMenu = true
            setExpanded(true)
        }
        guard let layout = activeLayout, let panel, let screen,
              layout.showsPanel, state.advanced.options.enabled else { return }
        let nextPresentation = state.presentation
        let kind = NotchMotion.transition(from: lastPresentation, to: nextPresentation)
        if lastPresentation != nextPresentation,
           kind == .detailEnter || kind == .detailReturn {
            navigationGraceUntil = ProcessInfo.processInfo.systemUptime + NotchMotion.navigationPointerGrace
            hover.reset(suppressUntilExit: false)
        }
        lastPresentation = nextPresentation
        let target = state.frame(in: layout)
        guard target != panel.frame || resize != nil else { return }
        if !state.experience.animates {
            stopResizing()
            panel.setFrame(target, display: true)
            return
        }
        guard target != resize?.target else { return }
        let now = CACurrentMediaTime()
        resize = NotchFrameMotion(from: panel.frame, to: target, at: now, replacing: resize,
                                  speed: state.advanced.options.motion, kind: kind)
        finishMotionInterval()
        let signpost = NotchPerformance.signpost
        if signpost.isEnabled {
            motionInterval = signpost.beginInterval("Notch frame transition", id: signpost.makeSignpostID(), "\(String(describing: kind))")
        }
        if displayLink == nil {
            // The compact window can be entirely behind the physical camera cutout.
            let link = screen.displayLink(target: self, selector: #selector(animatePanel))
            displayLink = link
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func animatePanel(_ link: CADisplayLink) {
        guard let panel, var resize else { stopResizing(); return }
        let timestamp = link.targetTimestamp
        if let lastDisplayTime {
            let gap = timestamp - lastDisplayTime
            if gap > 1.5 * max(link.duration, timestamp - link.timestamp) {
                NotchPerformance.signpost.emitEvent("Notch display link gap", "\(gap * 1_000) ms")
            }
        }
        lastDisplayTime = timestamp
        let sample = resize.advance(to: timestamp)
        self.resize = resize
        if panel.frame != sample.frame { panel.setFrame(sample.frame, display: true) }
        if sample.settled {
            stopResizing()
        }
    }

    private func stopResizing() {
        displayLink?.invalidate()
        displayLink = nil
        resize = nil
        lastDisplayTime = nil
        finishMotionInterval()
    }

    private func finishMotionInterval() {
        if let motionInterval {
            NotchPerformance.signpost.endInterval("Notch frame transition", motionInterval)
            self.motionInterval = nil
        }
    }

    @objc private func menuBeganTracking() { menuTracking = true }
    @objc private func menuEndedTracking() { menuTracking = false }

    private func containsPointer(_ point: NSPoint, in frame: NSRect, layout: DisplayLayout,
                                 hover: Bool) -> Bool {
        let local = CGPoint(x: point.x - frame.minX, y: max(0, frame.maxY - point.y))
        let bounds = CGRect(origin: .zero, size: frame.size)
        guard frame.insetBy(dx: 0, dy: hover ? -1 : 0).contains(point) else { return false }
        let chrome = layout.chrome(in: bounds)
        let shape = DynamicNotchSilhouette(capHeight: layout.capHeight, notched: layout.notchWidth != nil,
                                   radius: layout.radius, expansion: chrome.reveal)
        return chrome.contains(local, shape: shape, dockWidth: NotchDock.width,
                               hover: hover)
    }

    @objc private func checkPointer() {
        guard let layout = activeLayout, let panel, layout.showsPanel,
              state.advanced.options.enabled else { return }
        let point = pointerLocation()
        let buttonsPressed = NSEvent.pressedMouseButtons != 0
        if !buttonsPressed { pointerHeldInside = false }
        let inWindow = containsPointer(point, in: panel.frame, layout: layout, hover: false)
        if (!state.expanded || inWindow) && panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
        if hasModalInteraction(in: panel) || overChildWindow(of: panel, at: point) ||
           state.expanded && protectsOpenPanel(panel) {
            hover.reset(suppressUntilExit: false)
            return
        }
        if !state.expanded && anotherNotchWindowIsKey {
            clearArtworkHover()
            state.hoverAcknowledged = false
            hover.reset(suppressUntilExit: false)
            return
        }
        if !state.expanded && !panel.frame.insetBy(dx: 0, dy: -1).contains(point) {
            if state.hoverAcknowledged { state.hoverAcknowledged = false }
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            clearArtworkHover()
            mediaGesture.reset()
            suppressHoverForSwipe = false
            hover.reset(suppressUntilExit: false)
            return
        }
        if state.expanded && !inWindow && !buttonsPressed && !panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = true
        }
        let now = ProcessInfo.processInfo.systemUptime
        let cap = compactFrame(in: layout, actual: panel.frame)
        let onBaseCap = containsPointer(point, in: cap, layout: layout, hover: true)
        let onCap = onBaseCap || (!state.expanded && (state.hoverAcknowledged || state.compactMediaPreview) &&
            containsPointer(point, in: compactInputFrame(in: layout, actual: panel.frame), layout: layout, hover: true))
        let overPanel = state.expanded && containsPointer(point, in: panel.frame, layout: layout, hover: true)
        if state.expanded && !overPanel && now < navigationGraceUntil { return }
        if openedFromMenu {
            let destination = state.frame(in: layout)
            guard containsPointer(point, in: destination, layout: layout, hover: true) else { return }
            openedFromMenu = false
        }
        let dragging = state.fileDragInProgress
        if state.expanded && (defaults.bool(forKey: "Notch.pinOpen") || dragging) { return }
        if !onCap {
            mediaGesture.reset()
            suppressHoverForSwipe = false
        }
        let preview = layout.frame(for: .mediaPreview)
        let canPeek = !state.expanded && !dragging && state.compactActivity == .playback &&
            panel.frame.width <= preview.width + 0.5 && panel.frame.height <= preview.height + 0.5 &&
            state.compactMetadata != nil && NotchInteraction.showsCompactArtwork(in: defaults) &&
            NotchInteraction.flag("Notch.metadataPreview", in: defaults)
        let artworkX = cap.minX + NotchInteraction.artworkCenter(in: cap.width, cameraWidth: layout.notchWidth ?? 0)
        let artworkRadius = NotchInteraction.artworkSize / 2 + 3
        let overArtwork = canPeek && onCap && abs(point.x - artworkX) <= artworkRadius &&
            abs(point.y - cap.midY) <= artworkRadius
        if canPeek {
            let waitingForSwipe = !state.compactMediaPreview && mediaGesture.blocksHover(at: now)
            updateArtworkHover(overArtwork: overArtwork && !waitingForSwipe, now: now)
        }
        else { clearArtworkHover() }

        let acknowledges = !state.expanded && onCap && !dragging &&
            state.experience.animates && NotchInteraction.flag("Notch.hoverAcknowledgment", in: defaults)
        if state.hoverAcknowledged != acknowledges { state.hoverAcknowledged = acknowledges }
        let opensOnHover = NotchInteraction.flag("Notch.hoverEnabled", in: defaults, fallback: false)
        let blocksOpening = dragging || overArtwork || state.compactMediaPreview ||
            suppressHoverForSwipe || mediaGesture.blocksHover(at: now)
        // Pass the real cap hit separately so Escape remains suppressed until the pointer leaves it.
        if let open = hover.update(overCap: onCap, overPanel: overPanel, expanded: state.expanded,
                                   now: now,
                                   openDelay: NotchInteraction.delay("Notch.hoverDelay", in: defaults,
                                                                     fallback: NotchInteraction.hoverDelay),
                                   closeDelay: NotchInteraction.delay("Notch.collapseDelay", in: defaults,
                                                                      fallback: NotchInteraction.collapseDelay),
                                   allowOpening: opensOnHover && !blocksOpening) {
            if open { state.showPage(.home) }
            setExpanded(open)
        }
    }

    private var anotherNotchWindowIsKey: Bool {
        guard let key = NSApp.keyWindow else { return false }
        return key === settingsWindow || key === homeWindow
    }

    private func compactFrame(in layout: DisplayLayout, actual: NSRect) -> NSRect {
        let presentation = NotchPresentation(expanded: false, activity: state.compactActivity,
                                             tab: .today, widget: nil)
        let target = state.frame(in: layout, presentation: presentation)
        if state.expanded { return target }
        let width = min(actual.width, target.width)
        let height = min(actual.height, target.height)
        return NSRect(x: actual.midX - width / 2, y: actual.maxY - height, width: width, height: height)
    }

    private func compactInputFrame(in layout: DisplayLayout, actual: NSRect) -> NSRect {
        let target = state.compactMediaPreview ? layout.frame(for: .mediaPreview) :
            layout.frame(for: .hover(state.compactActivity), compactTimerLong: state.compactTimerLong)
        let width = min(actual.width, target.width)
        let height = min(actual.height, target.height)
        return NSRect(x: actual.midX - width / 2, y: actual.maxY - height, width: width, height: height)
    }

    private func clearArtworkHover() {
        artworkHover = ArtworkHover()
        if state.compactMediaPreview { state.compactMediaPreview = false }
    }

    private func updateArtworkHover(overArtwork: Bool, now: TimeInterval) {
        let visible = state.compactMediaPreview
        let delay = NotchInteraction.delay("Notch.metadataPreviewDelay", in: defaults, fallback: NotchInteraction.previewDelay)
        let shouldShow = artworkHover.update(overArtwork: overArtwork, visible: visible,
                                            now: now, delay: delay)
        if shouldShow != visible {
            state.compactMediaPreview = shouldShow
        }
    }

    private func handleCompactScroll(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return false }
        guard let panel, let layout = activeLayout, !state.expanded, !state.fileDragTargeted,
              !state.shelfDropTargeted, !menuTracking, NSApp.modalWindow == nil, !anotherNotchWindowIsKey,
              state.widgetIsEnabled(.media),
              NotchInteraction.flag("Notch.mediaSwipes", in: defaults),
              state.compactMetadata != nil,
              state.compactActivity == .playback || state.compactActivity == .focusPlayback,
              containsPointer(event.window === panel ? panel.convertPoint(toScreen: event.locationInWindow) : pointerLocation(),
                              in: compactInputFrame(in: layout, actual: panel.frame),
                              layout: layout, hover: false) else {
            mediaGesture.reset()
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        let consumed = mediaGesture.consumesScroll
        let command = mediaGesture.update(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                                          phase: event.phase, momentum: event.momentumPhase,
                                          precise: event.hasPreciseScrollingDeltas,
                                          invertedFromDevice: event.isDirectionInvertedFromDevice, now: now)
        if let command {
            suppressHoverForSwipe = true
            state.performCompactTransport(command)
        }
        return mediaGesture.consumesScroll || consumed && !event.phase.intersection([.ended, .cancelled]).isEmpty
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let display = NSMenuItem(title: "Display", action: nil, keyEquivalent: "")
        let displays = NSMenu()
        let automatic = item("Automatic", #selector(chooseDisplay))
        let preferred = defaults.string(forKey: "Cove.display")
        automatic.state = preferred == nil ? .on : .off
        displays.addItem(automatic)
        for screen in NSScreen.screens {
            let choice = item(screen.localizedName, #selector(chooseDisplay))
            choice.representedObject = screen.dynamicNotchIdentifier
            choice.state = screen.dynamicNotchIdentifier == preferred ? .on : .off
            displays.addItem(choice)
        }
        display.submenu = displays
        menu.addItem(display)
        let launch = item("Launch at Login", #selector(toggleLogin))
        let loginStatus = SMAppService.mainApp.status
        launch.state = loginStatus == .enabled ? .on : loginStatus == .requiresApproval ? .mixed : .off
        menu.addItem(launch)
        let alerts = item("Timer and Battery Alerts", #selector(toggleAlerts))
        alerts.state = state.alerts.enabled ? .on : .off
        menu.addItem(alerts)
        let workspace = item("Show Optional Workspace", #selector(toggleWorkspace))
        workspace.state = state.workspaceEnabled ? .on : .off
        menu.addItem(workspace)
        let appearance = item("Use Classic Black", #selector(toggleAppearance))
        appearance.state = state.classicAppearance ? .on : .off
        menu.addItem(appearance)
        menu.addItem(buildDynamicWeatherMenu())
        menu.addItem(.separator())
        menu.addItem(item("Open Home", #selector(openDashboard)))
        menu.addItem(item("Reminders Settings…", #selector(openReminders)))
        menu.addItem(item("Settings…", #selector(showSettings), key: ","))
        menu.addItem(item("Quit Dynamic Notch", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func chooseDisplay(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "Cove.display")
        updateDisplay()
    }

    @objc private func toggleAlerts() {
        state.toggleAlerts()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc private func toggleWorkspace() { state.workspaceEnabled.toggle() }

    @objc private func toggleAppearance() { state.classicAppearance.toggle() }

    private func buildDynamicWeatherMenu() -> NSMenuItem {
        let root = NSMenuItem(title: "Dynamic Weather", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let off = item("Off", #selector(turnOffDynamicWeather))
        off.state = !state.dynamicWeather.configuration.enabled ? .on : .off
        submenu.addItem(off)

        let sync = item("Follow Forecast", #selector(toggleDynamicWeatherSync))
        sync.state = (state.dynamicWeather.configuration.enabled && state.dynamicWeather.configuration.syncWithLocalWeather) ? .on : .off
        submenu.addItem(sync)
        submenu.addItem(.separator())

        for kind in DynamicWeatherKind.allCases {
            let entry = item(kind.rawValue, #selector(selectDynamicWeatherKind(_:)))
            entry.representedObject = kind.rawValue
            entry.state = state.dynamicWeather.selectedManualKind == kind ? .on : .off
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let presentation = item(state.dynamicWeather.presentationPaused ? "Resume Effects" : "Pause Effects for Screen Sharing",
                                #selector(toggleDynamicWeatherPresentationPause))
        presentation.isEnabled = state.dynamicWeather.configuration.enabled || state.dynamicWeather.presentationPaused
        submenu.addItem(presentation)
        submenu.addItem(item("Customize…", #selector(openDynamicWeatherSettings)))
        root.submenu = submenu
        return root
    }

    @objc private func turnOffDynamicWeather() { state.dynamicWeather.turnOff() }
    @objc private func toggleDynamicWeatherSync() { state.dynamicWeather.toggleSync() }
    @objc private func selectDynamicWeatherKind(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let kind = DynamicWeatherKind(rawValue: raw) else { return }
        state.dynamicWeather.select(kind: kind)
    }
    @objc private func openDynamicWeatherSettings() { showSettingsPage(.dynamicWeather) }
    @objc private func toggleDynamicWeatherPresentationPause() { state.dynamicWeather.presentationPaused.toggle() }

    @objc private func openDashboard() {
        guard state.advanced.options.enabled, activeLayout?.showsPanel == true else {
            showSettings()
            return
        }
        state.showPage(.home)
        openedFromMenu = true
        setExpanded(true)
        panel?.makeKey()
    }

    @objc private func openReminders() {
        settingsNavigation.widget = .reminders
        showSettingsPage(.widgets)
    }

    private func hasModalInteraction(in panel: DynamicNotchPanel) -> Bool {
        menuTracking || NSApp.modalWindow != nil || panel.attachedSheet != nil
    }

    private func overChildWindow(of panel: DynamicNotchPanel, at point: NSPoint) -> Bool {
        panel.childWindows?.contains { $0.isVisible && $0.frame.contains(point) } ?? false
    }

    private var pointerInteractionInProgress: Bool {
        pointerHeldInside && NSEvent.pressedMouseButtons != 0
    }

    private func protectsOpenPanel(_ panel: DynamicNotchPanel) -> Bool {
        let editingText = (panel.firstResponder as? NSTextView)?.isEditable == true
        return editingText || pointerInteractionInProgress || state.fileDragInProgress
    }

    private func handleEscape() -> Bool {
        guard state.expanded, let panel, !hasModalInteraction(in: panel),
              (panel.firstResponder as? NSTextInputClient)?.hasMarkedText() != true,
              !pointerInteractionInProgress, !state.fileDragInProgress,
              NotchInteraction.flag("Notch.dismissEscape", in: defaults) else { return false }
        if state.goBack() { keepOpenDuringNavigation() }
        else { setExpanded(false, suppressUntilExit: true) }
        return true
    }

    private func dismissOutside(at point: NSPoint) {
        guard let panel, let layout = activeLayout, !hasModalInteraction(in: panel),
              !defaults.bool(forKey: "Notch.pinOpen"),
              NotchInteraction.flag("Notch.dismissOutside", in: defaults),
              !protectsOpenPanel(panel), !overChildWindow(of: panel, at: point),
              !containsPointer(point, in: panel.frame, layout: layout, hover: false) else { return }
        clearArtworkHover()
        setExpanded(false, suppressUntilExit: true)
    }

    private func installApplicationMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Dynamic Notch")
        appMenu.addItem(item("About Dynamic Notch", #selector(showAbout)))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", #selector(showSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Quit Dynamic Notch", #selector(quit), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }

    @objc private func showSettings() { showSettingsPage(nil) }
    @objc private func showAbout() { showSettingsPage(.about) }

    private func openDefaultPage() {
        state.openDefaultPage()
        openedFromMenu = true
        setExpanded(true)
    }

    private func showSettingsPage(_ page: NotchSettings.Page?) {
        setExpanded(false, suppressUntilExit: true)
        if let page { settingsNavigation.page = page }
        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let available = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? NSSize(width: 960, height: 640)
            let size = NSSize(width: min(820, available.width), height: min(560, max(380, available.height - 40)))
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
            window.title = "Dynamic Notch Settings"
            window.identifier = NSUserInterfaceItemIdentifier("DynamicNotch.Settings")
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: min(685, size.width), height: min(428, size.height))
            window.appearance = state.experience.appearance.appKit
            let view = NotchSettings(state: state, settings: state.advanced, media: state.media,
                                     navigation: settingsNavigation, updateDisplay: { [weak self] in self?.updateDisplay() },
                                     editHome: { [weak self] in self?.showHomeEditor(returnToNotch: false) },
                                     diagnostics: { [weak self] in self?.diagnostics() ?? "" })
            let host = NSHostingView(rootView: view.defaultAppStorage(defaults))
            host.sizingOptions = []
            window.contentView = host
            let frameName = "DynamicNotch.Settings"
            if !window.setFrameUsingName(frameName) { window.center() }
            window.setFrameAutosaveName(frameName)
            settingsWindow = window
        }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        if !NSApp.isActive { window.orderFrontRegardless() }
    }

    private func diagnostics() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        let mode = state.advanced.options.polling.rawValue
        return ["Dynamic Notch \(version)", ProcessInfo.processInfo.operatingSystemVersionString,
                "Displays: \(NSScreen.screens.count)", "Polling: \(mode)",
                "Reduce Motion: \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "On" : "Off")"].joined(separator: "\n")
    }

    private func showHomeEditor(returnToNotch: Bool = true) {
        if homeWindow?.isVisible == true {
            homeWindow?.makeKeyAndOrderFront(nil)
            return
        }
        setExpanded(false, suppressUntilExit: true)
        let view = HomeEditor(state: state, draft: state.homeLayouts, cancel: { [weak self] in
            self?.homeWindow?.close()
        }, save: { [weak self] layouts in
            guard let self else { return }
            self.state.homeLayouts = layouts
            self.homeWindow?.close()
            if returnToNotch { self.openDashboard() }
            else { self.settingsWindow?.makeKeyAndOrderFront(nil) }
        })
        homeWindow = showWindow(homeWindow, title: "Edit Home", view: view)
    }

    private func showWindow<V: View>(_ existing: NSWindow?, title: String, view: V) -> NSWindow {
        let window = existing ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.contentView = NSHostingView(rootView: view)
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.media.stopBrowserMedia()
        state.media.flushHistory()
        state.prepareFocusForQuit()
        state.awake.stop()
        dynamicWeatherOverlay.stop()
        stopResizing()
        hoverTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let localClick { NSEvent.removeMonitor(localClick) }
        if let globalClick { NSEvent.removeMonitor(globalClick) }
        if let settingsShortcut { NSEvent.removeMonitor(settingsShortcut) }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

struct NotchHover {
    private var enteredAt: TimeInterval?
    private var exitedAt: TimeInterval?
    private var suppressed = false

    mutating func reset(suppressUntilExit: Bool) {
        enteredAt = nil
        exitedAt = nil
        suppressed = suppressUntilExit
    }

    mutating func update(overCap: Bool, overPanel: Bool, expanded: Bool, now: TimeInterval,
                         openDelay: Double = 0.12, closeDelay: Double = 0.18, allowOpening: Bool = true) -> Bool? {
        if !overCap { suppressed = false }
        if expanded {
            if overCap || overPanel {
                exitedAt = nil
            } else if let exitedAt {
                if now - exitedAt >= closeDelay { return false }
            } else {
                exitedAt = now
            }
        } else if overCap && !suppressed && allowOpening {
            if enteredAt == nil { enteredAt = now }
            if now - (enteredAt ?? now) >= openDelay { return true }
        } else {
            enteredAt = nil
        }
        return nil
    }
}

extension NSScreen {
    var dynamicNotchIdentifier: String? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
    }
}
