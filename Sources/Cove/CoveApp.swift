import AppKit
import SwiftUI
import Combine
import QuartzCore
import ServiceManagement

final class CovePanel: NSPanel {
    var dismissOnEscape: (() -> Bool)?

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
final class CoveAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let state: CoveState
    private let pointerLocation: () -> NSPoint
    private let defaults: UserDefaults
    private var panel: CovePanel?
    private var screen: NSScreen?
    private var status: NSStatusItem?
    private var hoverTimer: Timer?
    private var displayLink: CADisplayLink?
    private var resize: NotchFrameMotion?
    private var menuTracking = false
    private var pointerHeldInside = false
    private var presentationObserver: AnyCancellable?
    private var preferencesObserver: AnyCancellable?
    private var appliedOptions: NotchConfiguration?
    private lazy var dashboardHotKey = DashboardHotKey { [weak self] in self?.openDashboard() }
    private var localClick: Any?
    private var globalClick: Any?
    private var settingsWindow: NSWindow?
    private var dashboardWindow: NSWindow?
    private var homeWindow: NSWindow?
    private var immersiveWindow: NSWindow?
    private var hover = NotchHover()
    private var openedFromMenu = false

    override convenience init() {
        self.init(state: CoveState(), pointerLocation: { NSEvent.mouseLocation })
    }

    init(state: CoveState, pointerLocation: @escaping () -> NSPoint, defaults: UserDefaults = .standard) {
        self.state = state
        self.pointerLocation = pointerLocation
        self.defaults = defaults
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = CovePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.title = "Dynamic Notch"
        panel.dismissOnEscape = { [weak self] in
            guard let self, self.state.expanded, !self.menuTracking, NSApp.modalWindow == nil,
                  self.panel?.attachedSheet == nil else { return false }
            self.setExpanded(false, suppressUntilExit: true)
            return true
        }
        self.panel = panel

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let symbol = NSImage(systemSymbolName: "capsule.portrait.bottomhalf.filled", accessibilityDescription: "Dynamic Notch")
        symbol?.isTemplate = true
        status.button?.image = symbol
        status.button?.toolTip = "Hover at the notch to open Dynamic Notch"
        status.menu = NSMenu()
        status.menu?.delegate = self
        self.status = status

        NotificationCenter.default.addObserver(self, selector: #selector(updateDisplay),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateDisplay),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuBeganTracking),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuEndedTracking),
                                               name: NSMenu.didEndTrackingNotification, object: nil)
        updateDisplay()
        state.startSystemMonitoring()
        presentationObserver = Publishers.MergeMany([
            state.objectWillChange.eraseToAnyPublisher(), state.media.objectWillChange.eraseToAnyPublisher(),
            state.localQueue.objectWillChange.eraseToAnyPublisher(), state.timerBoard.objectWillChange.eraseToAnyPublisher(),
            state.agenda.objectWillChange.eraseToAnyPublisher(), state.advanced.objectWillChange.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () }.eraseToAnyPublisher()
        ])
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.updatePresentation() }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismissOutside() }
        localClick = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self else { return event }
            if let panel = self.panel, event.window === panel { self.pointerHeldInside = true }
            self.dismissOutside()
            return event
        }
        preferencesObserver = state.advanced.$options.receive(on: RunLoop.main).sink { [weak self] options in
            self?.apply(options)
        }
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
        if previous?.enabled != options.enabled || previous?.displays != options.displays ||
            previous?.defaultDisplay != options.defaultDisplay || previous?.radius != options.radius {
            if !options.enabled { setExpanded(false) }
            updateDisplay()
        }
    }

    private func displayLayout(_ screen: NSScreen) -> DisplayLayout {
        DisplayLayout(screen: screen, profile: state.advanced.profile(screen.coveIdentifier),
                      radius: state.advanced.options.radius)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !state.advanced.options.menuBarIcon || !state.advanced.options.enabled { showSettings() }
        else { openDashboard() }
        return false
    }

    @objc private func updateDisplay() {
        let preferred = defaults.string(forKey: "Cove.display")
        guard let chosen = NSScreen.screens.first(where: { $0.coveIdentifier == preferred })
                ?? NSScreen.screens.first(where: { DisplayLayout(screen: $0).notchWidth != nil })
                ?? NSScreen.main ?? NSScreen.screens.first, let panel else { return }
        screen = chosen
        state.refreshCompactActivity()
        let layout = displayLayout(chosen)
        stopResizing()
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary,
            layout.profile.fullscreen
                ? .fullScreenAuxiliary : .fullScreenNone]
        let root = CoveRoot(state: state, media: state.media, localPlayback: state.localQueue, layout: layout,
                            open: { [weak self] in self?.openFromCap() },
                            close: { [weak self] in self?.setExpanded(false, suppressUntilExit: true) },
                            editDashboard: { [weak self] in self?.showHomeEditor() },
                            editLibrary: { [weak self] in self?.showDashboardEditor() },
                            settings: { [weak self] in self?.showSettings() },
                            widgetSettings: { [weak self] widget in self?.showSettingsPage(widget == .media ? .media : widget == .clipboard ? .clipboard : .widgets) },
                            immersive: { [weak self] in self?.showImmersivePlayer() })
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(state.frame(in: layout), display: true)
        if state.advanced.options.enabled { panel.orderFrontRegardless() }
        else { panel.orderOut(nil) }
    }

    private func openFromCap() {
        guard let panel, panel.frame.contains(pointerLocation()) else { return }
        setExpanded(true)
    }

    private func setExpanded(_ open: Bool, suppressUntilExit: Bool = false) {
        guard let panel, state.expanded != open, !open || state.advanced.options.enabled else { return }
        hover.reset(suppressUntilExit: suppressUntilExit)
        state.expanded = open
        if !open { openedFromMenu = false }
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
        if shouldOpen, !state.expanded, state.advanced.options.enabled, !state.fileDragTargeted {
            state.tab = .media
            state.mediaSection = .player
            openedFromMenu = true
            setExpanded(true)
        }
        guard let screen, let panel, state.advanced.options.enabled else { return }
        let layout = displayLayout(screen)
        let target = state.frame(in: layout)
        guard target != resize?.target, target != panel.frame || resize != nil else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopResizing()
            panel.setFrame(target, display: true)
            panel.invalidateShadow()
            return
        }
        let now = CACurrentMediaTime()
        resize = NotchFrameMotion(from: panel.frame, to: target, at: now, replacing: resize,
                                  speed: state.advanced.options.motion)
        if displayLink == nil {
            let link = panel.displayLink(target: self, selector: #selector(animatePanel))
            displayLink = link
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func animatePanel(_ link: CADisplayLink) {
        guard let panel, let resize else { stopResizing(); return }
        let sample = resize.sample(at: link.targetTimestamp, speed: state.advanced.options.motion)
        panel.setFrame(sample.frame, display: true)
        if sample.settled {
            stopResizing()
            panel.invalidateShadow()
        }
    }

    private func stopResizing() {
        displayLink?.invalidate()
        displayLink = nil
        resize = nil
    }

    @objc private func menuBeganTracking() { menuTracking = true }
    @objc private func menuEndedTracking() { menuTracking = false }

    private func containsPointer(_ point: NSPoint, in frame: NSRect, layout: DisplayLayout,
                                 hover: Bool) -> Bool {
        let local = CGPoint(x: point.x - frame.minX, y: max(0, frame.maxY - point.y))
        let bounds = CGRect(origin: .zero, size: frame.size)
        guard frame.insetBy(dx: 0, dy: hover ? -1 : 0).contains(point) else { return false }
        let expanded = state.frame(in: layout, presentation: .expanded(state.tab, state.widget))
        let chrome = NotchChrome(bounds: bounds, compactHeight: layout.compactSize.height,
                                 expandedHeight: expanded.height)
        let shape = CoveSilhouette(capHeight: layout.capHeight, notched: layout.notchWidth != nil, radius: layout.radius)
        return chrome.contains(local, shape: shape, dockWidth: NotchDock.width(for: state.visibleTabs.count + 1),
                               hover: hover)
    }

    @objc private func checkPointer() {
        guard let screen, let panel, state.advanced.options.enabled else { return }
        let layout = displayLayout(screen)
        let point = pointerLocation()
        let modal = NSApp.modalWindow != nil || panel.attachedSheet != nil || menuTracking
        let overChild = panel.childWindows?.contains(where: { $0.isVisible && $0.frame.contains(point) }) ?? false
        if NSEvent.pressedMouseButtons == 0 { pointerHeldInside = false }
        if modal || overChild || pointerHeldInside { return }
        if state.expanded, panel.isKeyWindow, let editor = panel.firstResponder as? NSTextView, editor.isEditable {
            hover.reset(suppressUntilExit: false)
            return
        }

        let inWindow = containsPointer(point, in: panel.frame, layout: layout, hover: false)
        if inWindow && panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = false
        } else if !inWindow && NSEvent.pressedMouseButtons == 0 && !state.fileDragTargeted && !state.shelfDropTargeted {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        }
        let collapsed = NotchPresentation(expanded: false, activity: state.compactActivity, tab: state.tab, widget: state.widget)
        let onCap = containsPointer(point, in: state.expanded ? layout.frame(for: collapsed) : panel.frame,
                                    layout: layout, hover: true)
        let overPanel = state.expanded && containsPointer(point, in: panel.frame, layout: layout, hover: true)
        if openedFromMenu {
            guard overPanel else { return }
            openedFromMenu = false
        }
        if state.expanded && (defaults.bool(forKey: "Notch.pinOpen") || state.fileDragTargeted || state.shelfDropTargeted) { return }
        let enabled = defaults.object(forKey: "Notch.hoverEnabled") as? Bool ?? true
        if let open = hover.update(overCap: enabled && onCap, overPanel: onCap || overPanel, expanded: state.expanded,
                                   now: ProcessInfo.processInfo.systemUptime,
                                   openDelay: defaults.object(forKey: "Notch.hoverDelay") as? Double ?? 0.09,
                                   closeDelay: defaults.object(forKey: "Notch.collapseDelay") as? Double ?? 0.14) {
            if open {
                state.openCapDestination(preferMedia: defaults.object(forKey: "Notch.startOnMedia") as? Bool ?? false)
            }
            setExpanded(open)
        }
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
            choice.representedObject = screen.coveIdentifier
            choice.state = screen.coveIdentifier == preferred ? .on : .off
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
        menu.addItem(.separator())
        menu.addItem(item("Open Home", #selector(openDashboard)))
        menu.addItem(item("Open Reminders", #selector(openReminders)))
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

    @objc private func openDashboard() {
        guard state.advanced.options.enabled else { showSettings(); return }
        state.openWidget(nil)
        openedFromMenu = true
        setExpanded(true)
        panel?.makeKey()
    }

    @objc private func openReminders() {
        openDashboard()
        if state.expanded { state.openWidget(.reminders) }
    }

    private func dismissOutside() {
        let point = pointerLocation()
        guard !defaults.bool(forKey: "Notch.pinOpen"),
              defaults.object(forKey: "Notch.dismissOutside") as? Bool ?? true,
              !menuTracking, NSApp.modalWindow == nil, let panel, let screen,
              !containsPointer(point, in: panel.frame, layout: displayLayout(screen), hover: false),
              !(panel.childWindows?.contains { $0.isVisible && $0.frame.contains(point) } ?? false)
        else { return }
        setExpanded(false, suppressUntilExit: true)
    }

    @objc private func showSettings() { showSettingsPage(.general) }

    private func showSettingsPage(_ page: NotchSettings.Page) {
        setExpanded(false, suppressUntilExit: true)
        let displays = NSScreen.screens.compactMap { screen in screen.coveIdentifier.map { ($0, screen.localizedName) } }
        let view = NotchSettings(state: state, settings: state.advanced, media: state.media, displays: displays, updateDisplay: { [weak self] in self?.updateDisplay() },
                                 toggleLogin: { [weak self] in self?.toggleLogin() },
                                 editDashboard: { [weak self] in self?.showHomeEditor() },
                                 diagnostics: { [weak self] in self?.diagnostics() ?? "" }, page: page)
        settingsWindow = showWindow(settingsWindow, title: "Dynamic Notch Settings", view: view)
    }

    private func diagnostics() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        let mode = state.advanced.options.polling.rawValue
        return ["Dynamic Notch \(version)", ProcessInfo.processInfo.operatingSystemVersionString,
                "Displays: \(NSScreen.screens.count)", "Polling: \(mode)",
                "Reduce Motion: \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "On" : "Off")"].joined(separator: "\n")
    }

    private func showHomeEditor() {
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
            self.openDashboard()
        })
        homeWindow = showWindow(homeWindow, title: "Edit Home", view: view)
    }

    private func showDashboardEditor() {
        setExpanded(false, suppressUntilExit: true)
        if dashboardWindow?.isVisible == true {
            dashboardWindow?.makeKeyAndOrderFront(nil)
            return
        }
        let view = DashboardEditor(draft: state.dashboard, page: state.dashboardPage, cancel: { [weak self] in
            self?.dashboardWindow?.close()
        }, save: { [weak self] layout in
            self?.state.dashboard = layout
            self?.dashboardWindow?.close()
        })
        dashboardWindow = showWindow(dashboardWindow, title: "Widget Library Layout", view: view)
    }

    private func showImmersivePlayer() {
        guard immersiveWindow?.isVisible != true else { return }
        setExpanded(false, suppressUntilExit: true)
        let view = ImmersivePlayer(media: state.media) { [weak self] in self?.immersiveWindow?.close() }
        let window = showWindow(immersiveWindow, title: "Now Playing", view: view)
        immersiveWindow = window
        window.collectionBehavior = [.fullScreenPrimary]
        window.toggleFullScreen(nil)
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
        state.awake.stop()
        stopResizing()
        hoverTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let localClick { NSEvent.removeMonitor(localClick) }
        if let globalClick { NSEvent.removeMonitor(globalClick) }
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
                         openDelay: Double = 0.12, closeDelay: Double = 0.18) -> Bool? {
        if !overCap { suppressed = false }
        if expanded {
            if overCap || overPanel {
                exitedAt = nil
            } else if let exitedAt {
                if now - exitedAt >= closeDelay { return false }
            } else {
                exitedAt = now
            }
        } else if overCap && !suppressed {
            if let enteredAt {
                if now - enteredAt >= openDelay { return true }
            } else {
                enteredAt = now
            }
        } else {
            enteredAt = nil
        }
        return nil
    }
}

private extension NSScreen {
    var coveIdentifier: String? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
    }
}
